import AVFoundation
import SwiftUI

/// Mac (block 35): the Sound library (Bombo Library, AUD-04) as a tab of the workspace left of the video, like the
/// sound browser of a Mac editor. The same library as the iPhone's `SoundLibrarySheet`: Music, Sound effects and
/// Liked, categories, search (Cmd+F). Click a sound to hear it, click again or press Space to stop, double click
/// adds it at the playhead, or drag it onto the timeline (it lands where it is dropped). The heart keeps it in
/// Liked. Shown like the Media tab (block 29): tiles, rows with details or a plain list.
struct MacSoundLibrary: View {
    @ObservedObject var model: EditorModel
    @ObservedObject private var library = SoundLibrary.shared
    @ObservedObject private var preview = LibraryPreview.shared
    @Environment(\.mac) private var mac
    @AppStorage("macSoundsTab") private var tabRaw = SoundLibrary.Tab.sfx.rawValue
    @AppStorage("macSoundsView") private var viewRaw = MediaView.details.rawValue
    @State private var category: String?
    @State private var search = ""
    @State private var adding: String?
    @State private var info: LibraryItem?
    @FocusState private var searching: Bool

    private var tab: SoundLibrary.Tab { SoundLibrary.Tab(rawValue: tabRaw) ?? .sfx }
    private var view: MediaView { MediaView(rawValue: viewRaw) ?? .details }

    var body: some View {
        let items = library.list(tab, category: category, search: search)
        ScrollView {
            VStack(alignment: .leading, spacing: mac.pt(8)) {
                tabs
                searchField
                if tab != .liked { categories }
                viewBar
                status
                if let e = preview.error {
                    Text(verbatim: e)
                        .font(.pCaption.weight(.semibold)).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if items.isEmpty {
                    empty
                } else {
                    sounds(items)
                }
                footer
            }
            .padding(.horizontal, mac.pt(10))
            .padding(.vertical, mac.pt(10))
        }
        .contentMargins(.trailing, mac.pt(6), for: .scrollContent)
        // Cmd+F: into the search field (only while the library is in view)
        .background {
            Button("") { searching = true }
                .keyboardShortcut("f", modifiers: .command)
                .opacity(0)
                .accessibilityHidden(true)
        }
        .task { await library.refresh() }
        .onDisappear { preview.stop() }
        .onChange(of: tabRaw) { category = nil }
    }

    // MARK: Top

    /// Music, Sound effects, Liked: the same three as the iPhone.
    private var tabs: some View {
        HStack(spacing: mac.pt(4)) {
            tabButton(.music, "Music", "music.note")
            tabButton(.sfx, "Sound effects", "waveform")
            tabButton(.liked, "Liked", "heart.fill")
        }
    }

    private func tabButton(_ t: SoundLibrary.Tab, _ title: String, _ icon: String) -> some View {
        let on = tab == t
        return Button { tabRaw = t.rawValue } label: {
            HStack(spacing: mac.pt(5)) {
                Image(systemName: icon).font(.system(size: mac.pt(11), weight: .bold))
                Text(loc(title)).font(.pCaption.weight(.bold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(on ? .black : .white.opacity(0.85))
            .frame(maxWidth: .infinity).frame(height: mac.pt(28))
            .background(on ? Theme.accent : Theme.panel2, in: RoundedRectangle(cornerRadius: mac.pt(7)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var searchField: some View {
        HStack(spacing: mac.pt(8)) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
            TextField(loc("Search sounds"), text: $search)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($searching)
                .font(.pSubheadline)
                .foregroundStyle(.white)
                .onKeyPress(.escape) {
                    if search.isEmpty { searching = false } else { search = "" }
                    return .handled
                }
            if !search.isEmpty {
                Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted) }
                    .buttonStyle(.plain)
                    .help(loc("Clear"))
            }
        }
        .padding(.horizontal, mac.pt(10))
        .frame(height: mac.pt(30))
        .background(Theme.panel2, in: RoundedRectangle(cornerRadius: mac.pt(8)))
        .help("⌘F")
    }

    /// The categories of the tab, as small chips that wrap.
    private var categories: some View {
        WrapStack(spacing: mac.pt(4)) {
            chip(nil)
            ForEach(library.categories(tab), id: \.self) { chip($0) }
        }
    }

    private func chip(_ c: String?) -> some View {
        let on = category == c
        return Button { category = on ? nil : c } label: {
            HStack(spacing: mac.pt(4)) {
                if let c { Image(systemName: library.icon(category: c)).font(.system(size: mac.pt(10), weight: .bold)) }
                Text(verbatim: c.map(library.categoryName) ?? loc("All"))
            }
                .font(.pCaption.weight(.bold))
                .padding(.horizontal, mac.pt(9)).frame(height: mac.pt(22))
                .foregroundStyle(on ? .black : .white.opacity(0.9))
                .background(on ? Theme.accent : Theme.panel2, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    /// Tiles, rows with details or the list, like the Media tab.
    private var viewBar: some View {
        HStack(spacing: 4) {
            ForEach(MediaView.allCases, id: \.self) { v in
                Button { viewRaw = v.rawValue } label: {
                    Image(systemName: v.icon).font(.system(size: mac.pt(12), weight: .bold))
                        .foregroundStyle(view == v ? .black : .white.opacity(0.8))
                        .frame(width: mac.pt(30), height: mac.pt(24))
                        .background(view == v ? Theme.accent : Theme.panel2, in: RoundedRectangle(cornerRadius: mac.pt(6)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(loc(v.title))
                .accessibilityLabel(loc(v.title))
            }
            Spacer(minLength: 4)
            Text(loc("Click to hear, double-click to add, or drag onto the timeline."))
                .font(.pCaption2.weight(.semibold)).foregroundStyle(Theme.muted)
                .lineLimit(2).multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Online or not: the sounds inside the app always work, downloaded ones too.
    @ViewBuilder private var status: some View {
        if library.refreshing && library.items.isEmpty {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small).tint(.white)
                Text(loc("Loading the library…")).font(.pCaption.weight(.semibold)).foregroundStyle(Theme.muted)
            }
        } else if !library.online && !library.refreshing {
            Label(loc("Offline: the sounds inside the app and the ones you used before still work."),
                  systemImage: "wifi.slash")
                .font(.pCaption.weight(.semibold)).foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(loc(tab == .liked ? "Click the heart on a sound to keep it here." : "Nothing found."))
                .font(.pSubheadline.weight(.semibold)).foregroundStyle(Theme.muted)
            if !library.online && tab != .liked {
                Text(loc("Only the sounds inside the app for now. Connect to the internet for the whole library."))
                    .font(.pCaption).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, mac.pt(8))
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: mac.pt(8)) {
            MacSliderRow(title: "Preview volume", value: $preview.volume, range: 0...1,
                         display: { "\(Int(($0 * 100).rounded())) %" },
                         reset: { preview.volume = 0.8 }, icon: "speaker.wave.2")
            Text(loc("Every sound here is CC0 or public domain: it can stay in your video, no credits needed."))
                .font(.pCaption2).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, mac.pt(10))
    }

    // MARK: Sounds

    /// Library v2: grouped like the iPhone, by category in All and in a search, by subtype inside one category.
    /// Liked stays one list, in the order the sounds were liked.
    @ViewBuilder
    private func sounds(_ items: [LibraryItem]) -> some View {
        if tab == .liked {
            group(items)
        } else {
            VStack(alignment: .leading, spacing: mac.pt(6)) {
                ForEach(library.sections(items, category: category)) { section in
                    if let t = section.title {
                        HStack(spacing: mac.pt(5)) {
                            if let i = sectionIcon(section) {
                                Image(systemName: i).font(.system(size: mac.pt(10), weight: .bold)).foregroundStyle(Theme.accent)
                            }
                            Text(verbatim: t)
                                .font(.pCaption.weight(.heavy)).foregroundStyle(Theme.muted)
                                .textCase(.uppercase)
                        }
                        .padding(.top, mac.pt(6))
                        .accessibilityAddTraits(.isHeader)
                    }
                    group(section.items)
                }
            }
        }
    }

    /// The icon of a section: the subtype's inside a category, the category's otherwise.
    private func sectionIcon(_ s: SoundLibrary.Section) -> String? {
        guard let first = s.items.first else { return nil }
        if category != nil, let sub = first.subtype { return library.icon(category: first.category, subtype: sub) }
        return library.icon(category: first.category)
    }

    @ViewBuilder
    private func group(_ items: [LibraryItem]) -> some View {
        switch view {
        case .tiles:
            LazyVGrid(columns: [GridItem(.adaptive(minimum: mac.pt(104)), spacing: mac.pt(6))], spacing: mac.pt(6)) {
                ForEach(items) { item in sound(item) { tile(item) } }
            }
        case .details:
            LazyVStack(spacing: mac.pt(2)) {
                ForEach(items) { item in sound(item) { detailRow(item) } }
            }
        case .list:
            LazyVStack(spacing: 0) {
                ForEach(items) { item in sound(item) { listRow(item) } }
            }
        }
    }

    /// What every sound does, whatever it looks like: click hears it, double click adds it at the playhead, drag
    /// puts it on the timeline, right click has the rest.
    private func sound<V: View>(_ item: LibraryItem, @ViewBuilder _ look: () -> V) -> some View {
        look()
            .background(preview.playingID == item.id ? Theme.panel2 : .clear, in: RoundedRectangle(cornerRadius: mac.pt(8)))
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { add(item) }
            .onTapGesture { preview.toggle(item) }
            .draggable(DragItem.bomboSound(item.id).text)
            .contextMenu { menu(item) }
            .popover(item: Binding(get: { info?.id == item.id ? info : nil }, set: { info = $0 })) { i in
                LibraryInfo(item: i).frame(width: 340, height: 300)
            }
            .help(item.displayTitle)
    }

    @ViewBuilder
    private func menu(_ item: LibraryItem) -> some View {
        Button { preview.toggle(item) } label: {
            Label(loc(preview.playingID == item.id ? "Stop" : "Play"),
                  systemImage: preview.playingID == item.id ? "stop.fill" : "play.fill")
        }
        Button { add(item) } label: { Label(loc("Add at the playhead"), systemImage: "plus.circle") }
        Button { library.toggleLike(item) } label: {
            Label(loc(library.isLiked(item) ? "Unlike" : "Like"), systemImage: library.isLiked(item) ? "heart.slash" : "heart")
        }
        Divider()
        Button { info = item } label: { Label(loc("License"), systemImage: "info.circle") }
    }

    /// The round play / stop / progress badge.
    private func badge(_ item: LibraryItem, size: CGFloat) -> some View {
        let playing = preview.playingID == item.id
        let busy = preview.loadingID == item.id || adding == item.id || library.downloading.contains(item.id)
        return ZStack {
            RoundedRectangle(cornerRadius: mac.pt(6)).fill(playing ? Theme.accent : Theme.panel2)
            if busy {
                ProgressView().controlSize(.small).tint(.white)
            } else {
                Image(systemName: playing ? "stop.fill" : library.icon(item))
                    .font(.system(size: size * 0.38, weight: .bold))
                    .foregroundStyle(playing ? .black : .white.opacity(0.85))
            }
        }
        .frame(width: size, height: size)
    }

    private func heart(_ item: LibraryItem) -> some View {
        let liked = library.isLiked(item)
        return Button { library.toggleLike(item) } label: {
            Image(systemName: liked ? "heart.fill" : "heart")
                .font(.system(size: mac.pt(12), weight: .semibold))
                .foregroundStyle(liked ? Theme.accent : .white.opacity(0.6))
                .frame(width: mac.pt(24), height: mac.pt(24))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(loc(liked ? "Unlike" : "Like"))
    }

    /// Not on this Mac yet: it downloads once on the first click and then works offline.
    @ViewBuilder
    private func cloud(_ item: LibraryItem) -> some View {
        if library.localFile(item) == nil {
            Image(systemName: "icloud.and.arrow.down")
                .font(.pCaption2.weight(.bold)).foregroundStyle(Theme.muted)
                .help(loc("Not downloaded"))
        }
    }

    private func meta(_ item: LibraryItem) -> String {
        var parts = [library.subtypeName(item) ?? library.categoryName(item.category), SoundLibrarySheet.length(item.duration)]
        if let bpm = item.bpm, bpm > 0 { parts.append("\(Int(bpm.rounded())) BPM") }
        return parts.joined(separator: " · ")
    }

    private func tile(_ item: LibraryItem) -> some View {
        VStack(alignment: .leading, spacing: mac.pt(4)) {
            badge(item, size: mac.pt(44))
                .frame(maxWidth: .infinity)
                .frame(height: mac.pt(56))
                .background(Theme.panel2.opacity(0.5), in: RoundedRectangle(cornerRadius: mac.pt(8)))
                .overlay(alignment: .topTrailing) { heart(item) }
                .overlay(alignment: .bottomLeading) { cloud(item).padding(mac.pt(5)) }
            Text(verbatim: item.displayTitle).font(.pCaption.weight(.semibold)).lineLimit(1)
            Text(verbatim: SoundLibrarySheet.length(item.duration))
                .font(.pCaption2.weight(.semibold).monospacedDigit()).foregroundStyle(Theme.muted)
        }
        .padding(mac.pt(4))
    }

    private func detailRow(_ item: LibraryItem) -> some View {
        HStack(spacing: mac.pt(8)) {
            badge(item, size: mac.pt(34))
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: item.displayTitle).font(.pSubheadline.weight(.semibold)).lineLimit(1)
                HStack(spacing: 5) {
                    Text(verbatim: meta(item)).lineLimit(1)
                    cloud(item)
                }
                .font(.pCaption.weight(.semibold).monospacedDigit()).foregroundStyle(.white.opacity(0.7))
                Text(verbatim: "\(item.licenseName) · \(item.author)")
                    .font(.pCaption2.weight(.semibold)).foregroundStyle(Theme.muted).lineLimit(1)
                if item.mayGetFlagged {
                    Label(loc("Platforms may flag it by mistake"), systemImage: "exclamationmark.triangle")
                        .font(.pCaption2.weight(.semibold)).foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 0)
            heart(item)
        }
        .padding(mac.pt(5))
    }

    private func listRow(_ item: LibraryItem) -> some View {
        HStack(spacing: mac.pt(8)) {
            Image(systemName: preview.playingID == item.id ? "stop.fill" : "play.fill")
                .font(.system(size: mac.pt(9), weight: .bold))
                .foregroundStyle(preview.playingID == item.id ? Theme.accent : Theme.muted)
                .frame(width: mac.pt(12))
            Text(verbatim: item.displayTitle).font(.pSubheadline.weight(.semibold)).lineLimit(1)
            if preview.loadingID == item.id || adding == item.id || library.downloading.contains(item.id) {
                ProgressView().controlSize(.mini).tint(.white)
            }
            cloud(item)
            Spacer(minLength: 4)
            Text(verbatim: SoundLibrarySheet.length(item.duration))
                .font(.pCaption.weight(.semibold).monospacedDigit()).foregroundStyle(Theme.muted)
            heart(item)
        }
        .padding(.horizontal, mac.pt(5)).padding(.vertical, mac.pt(3))
    }

    // MARK: Adding

    /// Double click or the menu: at the playhead, as a normal sound.
    private func add(_ item: LibraryItem) {
        preview.stop()
        model.pause()
        adding = item.id
        Task {
            defer { adding = nil }
            await model.addLibrarySound(item)
        }
    }
}

/// Mac: the library's preview, one sound at a time. Shared so Space (Play / Pause) stops a preview before it plays
/// the timeline, and so leaving the tab stops it.
@MainActor
final class LibraryPreview: ObservableObject {
    static let shared = LibraryPreview()

    @Published private(set) var playingID: String?
    @Published private(set) var loadingID: String?
    @Published var error: String?
    /// How loud the preview plays (remembered), not the sound's volume on the timeline.
    @Published var volume: Double = UserDefaults.standard.object(forKey: "macLibraryPreviewVolume") as? Double ?? 0.8 {
        didSet {
            player?.volume = Float(volume)
            UserDefaults.standard.set(volume, forKey: "macLibraryPreviewVolume")
        }
    }
    private var player: AVAudioPlayer?
    private var ending: Task<Void, Never>?

    /// Click on a sound: plays it (downloading it first if it isn't here), a click on the playing one stops it.
    func toggle(_ item: LibraryItem) {
        if playingID == item.id || loadingID == item.id { stop(); return }
        stop()
        error = nil
        loadingID = item.id
        Task {
            defer { if loadingID == item.id { loadingID = nil } }
            do {
                let url = try await SoundLibrary.shared.file(item)
                guard loadingID == item.id else { return }   // another sound was clicked meanwhile
                let p = try AVAudioPlayer(contentsOf: url)
                p.volume = Float(volume)
                p.play()
                player = p
                playingID = item.id
                // the badge goes back to play when the sound is over
                ending = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(p.duration + 0.2))
                    guard !Task.isCancelled, let self, self.playingID == item.id, self.player?.isPlaying != true else { return }
                    self.stop()
                }
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    /// Stops the preview. True when something was playing or loading (Space then does nothing else).
    @discardableResult
    func stop() -> Bool {
        let was = playingID != nil || loadingID != nil
        ending?.cancel()
        ending = nil
        player?.stop()
        player = nil
        playingID = nil
        loadingID = nil
        return was
    }
}

extension EditorModel {
    /// A sound of the library at the playhead, as a normal sound (downloaded first if it isn't on this device).
    func addLibrarySound(_ item: LibraryItem) async {
        do {
            let url = try await SoundLibrary.shared.file(item)
            await addAudioFile(url, name: item.title)
        } catch is CancellationError {
        } catch {
            showToast(error.localizedDescription)
        }
    }
}
