import SwiftUI
import UniformTypeIdentifiers

/// A font picked in the picker: a built-in kind, or a family's file (PostScript name) at a weight.
struct FontChoice {
    var font: CaptionFont
    var name: String?
    var weight: Double?

    func apply(_ s: inout CaptionStyle) {
        s.font = font
        s.fontName = name
        s.fontWeight = weight
    }
}

/// The picker's tabs: your liked fonts, your imported fonts, then by look.
enum FontTab: Hashable {
    case liked, imported, look(FontLook)

    var key: String {
        switch self {
        case .liked: return "liked"
        case .imported: return "imported"
        case .look(let l): return l.rawValue
        }
    }

    init(key: String) {
        switch key {
        case "liked": self = .liked
        case "imported": self = .imported
        default: self = .look(FontLook(rawValue: key) ?? .clean)
        }
    }

    static var all: [FontTab] { [.liked, .imported] + FontLook.allCases.map { .look($0) } }
}

/// What the picker shares between its fixed header and its grid: likes, the tab, and turning a tap into a pick.
enum FontPicking {
    static let likedKey = "likedFonts"
    static let tabKey = "fontTab"

    /// The phone's own fonts, each with the look it fits.
    static let builtIn: [(font: CaptionFont, title: String, look: FontLook)] = [
        (.heavy, "System", .clean), (.rounded, "Rounded", .round), (.condensed, "Helvetica", .fat), (.avenir, "Avenir", .clean),
        (.futura, "Futura", .round), (.serif, "New York", .elegant), (.typewriter, "Typewriter", .technical), (.mono, "Mono", .technical),
    ]

    static func key(_ f: CaptionFont) -> String { "builtin." + f.rawValue }

    /// Liked fonts as family ids (older likes were single files: they count for their family).
    @MainActor static func liked(_ raw: String) -> [String] {
        var out: [String] = []
        for k in raw.split(separator: ",").map(String.init) {
            let id = k.hasPrefix("builtin.") || FontCatalog.families.contains(where: { $0.id == k }) ? k
                : (FontCatalog.lookup(k, weight: nil)?.family.id ?? k)
            if !out.contains(id) { out.append(id) }
        }
        return out
    }

    /// The key of the font a style uses (its family, or the built-in kind).
    @MainActor static func currentKey(_ s: CaptionStyle) -> String {
        if let l = FontCatalog.lookup(s.fontName, weight: s.fontWeight) { return l.family.id }
        return key(s.font)
    }

    static func weightName(_ w: Double) -> String {
        switch Int(w.rounded()) {
        case 100: return "Thin"
        case 200: return "Extra Light"
        case 300: return "Light"
        case 400: return "Regular"
        case 500: return "Medium"
        case 600: return "Semi Bold"
        case 700: return "Bold"
        case 800: return "Extra Bold"
        case 900: return "Black"
        default: return "\(Int(w.rounded()))"
        }
    }
}

/// The Font settings: the font (a big bubble with its name in the font itself; tap it for all the fonts), its
/// thickness and italic. Changes show in the bubble and on the video right away.
struct FontMenu: View {
    let style: CaptionStyle
    /// What the font tiles show: the text itself (first line, shortened) or "Aa".
    let sample: String
    /// A font picked (one undo step).
    let pick: (FontChoice) -> Void
    /// While the thickness slider moves (one undo step for the whole slide).
    var began: (() -> Void)? = nil
    var live: ((FontChoice) -> Void)? = nil
    var ended: (() -> Void)? = nil

    @ObservedObject private var library = FontLibrary.shared
    @State private var browsing = false
    /// All the fonts pulled up to nearly the whole screen. They always open small, with the video in view.
    @State private var tall = false
    @Environment(\.panelHeight) private var panelHeight

    var body: some View {
        let cur = FontCatalog.lookup(style.fontName, weight: style.fontWeight)
        // one row: the font bubble, its thickness next to it, an italic button when the font has italics
        HStack(spacing: 12) {
            Button { tall = false; browsing = true } label: { bubble(cur) }
                .buttonStyle(.plain)
                .frame(width: 158)
            thickness(cur)
            if let cur, cur.family.hasItalic { italicButton(cur) }
        }
        .panelMenu(isPresented: $browsing, height: panelHeight, tall: $tall) {
            FontBrowser(style: style, sample: sample, tall: $tall, pick: pick)
        }
        .onAppear { if Demo.mode?.hasPrefix("fonts") == true { browsing = true } }
    }

    private func italicButton(_ cur: (family: FontFamily, weight: Double, italic: Bool)) -> some View {
        Button {
            let r = cur.family.resolve(weight: cur.weight, italic: !cur.italic)
            pick(FontChoice(font: style.font, name: r.face.ps, weight: r.weight))
        } label: {
            Image(systemName: "italic")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(cur.italic ? Color.black : .white)
                .frame(width: 42, height: 42)
                .background(cur.italic ? Theme.accent : Theme.panel2, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(loc("Italic"))
        .accessibilityAddTraits(cur.italic ? .isSelected : [])
        .sensoryFeedback(.selection, trigger: cur.italic)
    }

    /// The font's name, written in the font, at its thickness and slant.
    private func bubble(_ cur: (family: FontFamily, weight: Double, italic: Bool)?) -> some View {
        let title: String
        let ui: UIFont
        if let cur {
            let r = cur.family.resolve(weight: cur.weight, italic: cur.italic)
            title = cur.family.title
            ui = FontCatalog.font(r.face.ps, weight: r.weight, size: 20) ?? .systemFont(ofSize: 20, weight: .bold)
        } else {
            title = loc(FontPicking.builtIn.first { $0.font == style.font }?.title ?? "System")
            ui = CaptionRenderer.uiFont(style.font, size: 20)
        }
        return HStack(spacing: 6) {
            Text(verbatim: title)
                .font(Font(ui as CTFont))
                .lineLimit(1).minimumScaleFactor(0.5)
            Spacer(minLength: 2)
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.muted)
        }
        .foregroundStyle(.white)
        .padding(.leading, 16).padding(.trailing, 12)
        .frame(maxWidth: .infinity, minHeight: 50)
        .background(Theme.panel2, in: Capsule())
    }

    /// Thin to heavy on the app's slider: smooth on a weight axis, in steps when the font has separate weights.
    @ViewBuilder
    private func thickness(_ cur: (family: FontFamily, weight: Double, italic: Bool)?) -> some View {
        // the slider snaps to the weights the font really has (named steps on a weight axis), lightest to heaviest
        let ws = cur?.family.weights(italic: cur?.italic ?? false) ?? []
        let range: ClosedRange<Double> = (ws.first ?? 0)...max(ws.last ?? 1, (ws.first ?? 0) + 1)
        let usable = cur != nil && ws.count > 1
        // the weight's name above the slider (Light, Bold...), "Thickness" when the font has only one
        let label: String = usable ? weightLabel(cur) : loc("Thickness")
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: label)
                .font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
                .lineLimit(1).minimumScaleFactor(0.7)
            BSlider(value: Binding(get: { cur.map { nearest($0.weight, in: ws) } ?? 0.5 }, set: { w in
                guard let cur else { return }
                let snapped = nearest(w, in: ws)
                guard abs(snapped - nearest(cur.weight, in: ws)) > 0.5 else { return }
                UISelectionFeedbackGenerator().selectionChanged()
                let r = cur.family.resolve(weight: snapped, italic: cur.italic)
                let choice = FontChoice(font: style.font, name: r.face.ps, weight: r.weight)
                if let live { live(choice) } else { pick(choice) }
            }), in: range, onEditingChanged: { e in if e { began?() } else { ended?() } })
            .disabled(!usable)
        }
    }

    private func weightLabel(_ cur: (family: FontFamily, weight: Double, italic: Bool)?) -> String {
        guard let cur else { return "" }
        return loc(FontPicking.weightName(nearestStep(cur.weight)))
    }

    private func nearest(_ w: Double, in ws: [Double]) -> Double {
        ws.min { abs($0 - w) < abs($1 - w) } ?? w
    }

    /// The named weight closest to a value (Light, Regular, Bold...).
    private func nearestStep(_ w: Double) -> Double { (w / 100).rounded() * 100 }
}

/// All the fonts, a layer above the Font settings: tabs (heart Liked, folder Imported, then by look) and tiles
/// showing your words in each font. Tap to pick, double tap the font you have to like it.
struct FontBrowser: View {
    let style: CaptionStyle
    let sample: String
    /// Pulled up to nearly the whole screen (`panelMenu`).
    @Binding var tall: Bool
    let pick: (FontChoice) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.closeMenu) private var closeMenu
    @ObservedObject private var library = FontLibrary.shared
    @AppStorage(FontPicking.likedKey) private var likedRaw = ""
    @AppStorage(FontPicking.tabKey) private var tabRaw = "clean"
    /// The search field is open, and what is written in it.
    @State private var searching = false
    @State private var search = ""
    @FocusState private var typing: Bool
    @State private var keyboard: CGFloat = 0
    @State private var lastTap: (key: String, time: Date)?
    @State private var shrinking: Task<Void, Never>?
    @State private var importing = false
    @State private var importNote: String?
    /// Files being read (one still in iCloud takes a moment).
    @State private var bringing: [URL]?

    private var tab: FontTab { FontTab(key: tabRaw) }
    private var liked: [String] { FontPicking.liked(likedRaw) }
    private var current: (family: FontFamily, weight: Double, italic: Bool)? { FontCatalog.lookup(style.fontName, weight: style.fontWeight) }

    private var shown: String {
        let line = sample.split(separator: "\n").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        let t = line.isEmpty ? "Aa" : line
        let s = style.caps ? t.uppercased() : t
        return s.count > 14 ? String(s.prefix(13)) + "…" : s
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                if searching {
                    searchField
                } else {
                    Text("Fonts").font(.title3.weight(.heavy))
                    searchButton
                    Spacer()
                }
                EndButton(end: .done) { if let closeMenu { closeMenu() } else { dismiss() } }
            }
            .pullsMenu()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(FontTab.all, id: \.self) { t in tabButton(t, on: tab == t && !finding) }
                }
            }
            ScrollView {
                Group { if finding { results } else { content } }.padding(.bottom, 30 + keyboard)
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        // the search field's keyboard and the one in Files must not count as typing in the panel (FilesPicker)
        .onChange(of: importing || searching) { _, on in FilesPicker.open = on }
        .onDisappear { FilesPicker.open = false }
        .task { await demo() }
        // small, there is no room for the fonts and the keyboard
        .onChange(of: tall) { _, on in if !on { typing = false } }
        .onChange(of: typing) { _, on in if on { grow(true) } }
        // iPad: the panel doesn't move for the keyboard, the last fonts scroll above it
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { n in
            guard Device.pad, let f = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            keyboard = Device.keyboardOverlap(f)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.font], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result, !urls.isEmpty else { return }
            importNote = nil
            bringing = urls
        }
        .task(id: bringing) {
            guard let urls = bringing else { return }
            let got = await library.bring(urls)
            // closed meanwhile: new fonts are in, but nothing gets picked behind your back
            guard !Task.isCancelled else { return }
            bringing = nil
            importNote = got.note
            if let k = got.only {
                let r = k.family.resolve(weight: k.weight, italic: k.italic)
                if style.fontName != r.face.ps || style.fontWeight != r.weight {
                    pick(FontChoice(font: style.font, name: r.face.ps, weight: r.weight))
                }
                grow(false)
            }
            let good = !got.added.isEmpty || got.only != nil
            UINotificationFeedbackGenerator().notificationOccurred(good ? .success : .warning)
        }
    }

    private func tabButton(_ t: FontTab, on: Bool) -> some View {
        Button {
            if searching { endSearch() }
            tabRaw = t.key
        } label: {
            Group {
                switch t {
                case .liked: Image(systemName: "heart.fill").font(.system(size: 12, weight: .bold)).frame(width: 16)
                case .imported: Image(systemName: "folder.fill").font(.system(size: 12, weight: .bold)).frame(width: 16)
                case .look(let l): Text(loc(l.title)).font(.footnote.weight(.bold)).lineLimit(1)
                }
            }
            .foregroundStyle(on ? .black : .white.opacity(0.85))
            .padding(.horizontal, 11).frame(height: 26)
            .background(on ? Color.white : Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(loc(Self.title(t)))
    }

    // MARK: Search (iOS 1.6 18)

    /// Something is written in the search field: the fonts with that name show instead of the tab.
    private var finding: Bool { searching && !FontSearch.plain(search).isEmpty }

    private var searchButton: some View {
        Button {
            // before the keyboard comes, so the panel under this one stays as it is
            FilesPicker.open = true
            searching = true
        } label: {
            Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(Theme.panel2, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .padding(-6)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(loc("Search fonts"))
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
            TextField(loc("Search fonts"), text: $search)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($typing)
                .onAppear { typing = true }
            Button { endSearch() } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted)
                    .frame(width: 40, height: 40).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(loc("Close search"))
        }
        .padding(.leading, 12).frame(height: 40)
        .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 10))
        // as tall as the title row, so nothing under it moves
        .padding(.vertical, -4)
    }

    private func grow(_ on: Bool) {
        guard tall != on else { return }
        withAnimation(.spring(duration: 0.32, bounce: 0.08)) { tall = on }
    }

    /// A font tapped in the large window: small again, to see it on the video. A moment later, so a double tap can
    /// still like it (and then the window stays, to go on looking).
    private func shrinkSoon() {
        guard tall else { return }
        shrinking = Task {
            try? await Task.sleep(for: .seconds(0.4))
            if !Task.isCancelled { grow(false) }
        }
    }

    private func endSearch() {
        typing = false
        searching = false
        search = ""
    }

    @ViewBuilder
    private var results: some View {
        let hits = FontSearch.find(search, in: FontCatalog.families)
        VStack(alignment: .leading, spacing: 12) {
            if hits.isEmpty { note("No font with that name here. Add your own:") }
            grid {
                ForEach(hits) { hit in
                    switch hit {
                    case .builtIn(let f, let title): builtInTile(f, title)
                    case .family(let fam, let cut): familyTile(fam, weight: nil, cut: cut)
                    }
                }
                if hits.isEmpty { importTile }
            }
            if let importNote { note(importNote) }
        }
    }

    static func title(_ t: FontTab) -> String {
        switch t {
        case .liked: return "Liked"
        case .imported: return "Imported"
        case .look(let l): return l.title
        }
    }

    @ViewBuilder
    private var content: some View {
        switch tab {
        case .liked:
            let picks = liked
            if picks.isEmpty {
                note("Double tap the font you have picked: it shows up here for quick access.")
            } else {
                grid {
                    ForEach(picks, id: \.self) { k in
                        if let b = FontPicking.builtIn.first(where: { FontPicking.key($0.font) == k }) {
                            builtInTile(b.font, b.title)
                        } else if let fam = FontCatalog.families.first(where: { $0.id == k }) {
                            familyTile(fam, weight: nil)
                        }
                    }
                }
            }
        case .imported:
            VStack(alignment: .leading, spacing: 12) {
                grid {
                    importTile
                    ForEach(library.families) { fam in
                        familyTile(fam, weight: nil)
                            .contextMenu {
                                Button(role: .destructive) { library.remove(fam) } label: { Label("Remove font", systemImage: "trash") }
                            }
                    }
                }
                if let importNote { note(importNote) }
                note("Add .ttf or .otf files from Files. Hold an added font to remove it. Use only fonts you have the rights to.")
            }
        case .look(let look):
            VStack(alignment: .leading, spacing: 12) {
                grid {
                    ForEach(FontCatalog.bundled.filter { $0.looks.contains(look) }) { fam in
                        familyTile(fam, weight: previewWeight(fam, look))
                    }
                    ForEach(FontPicking.builtIn.filter { $0.look == look }, id: \.font) { b in builtInTile(b.font, b.title) }
                }
                note("Fonts from Google Fonts, free to use in your videos.")
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(loc(text)).font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func grid<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        LazyVGrid(columns: Device.grid(3, spacing: 8, padMin: 190), spacing: 8) { content() }
    }

    /// Light shows each family at its light end, Fat at its heaviest, the others at the weight it starts with.
    private func previewWeight(_ fam: FontFamily, _ look: FontLook) -> Double {
        let ws = fam.weights(italic: false)
        switch look {
        case .light: return ws.first { $0 >= 300 } ?? ws.first ?? fam.defaultWeight
        case .fat: return ws.last ?? fam.defaultWeight
        default: return fam.defaultWeight
        }
    }

    private var importTile: some View {
        Button { importing = true } label: {
            VStack(spacing: 4) {
                if bringing != nil {
                    ProgressView().tint(.white).frame(height: 24)
                } else {
                    Image(systemName: "plus").font(.system(size: 20, weight: .bold))
                }
                Text("Add font").font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7).opacity(0.7)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .disabled(bringing != nil)
    }

    private func builtInTile(_ f: CaptionFont, _ title: String) -> some View {
        tile(font: CaptionRenderer.uiFont(f, size: 22), title: loc(title), key: FontPicking.key(f),
             on: style.fontName == nil && style.font == f) {
            pick(FontChoice(font: f, name: nil, weight: nil))
        }
    }

    /// A family's tile, in the weight this tab shows (or the one it is set to when it is the font you have). `cut`: the
    /// weight and slant written in the search, the tile shows and picks exactly that one.
    private func familyTile(_ fam: FontFamily, weight: Double?, cut: FontSearch.Cut? = nil) -> some View {
        let cur = current?.family.id == fam.id ? current : nil
        // picked from a look tab: the weight that tab shows; the italic stays when the family has one
        let keepItalic = (current?.italic ?? false) && fam.hasItalic
        let target = fam.resolve(weight: cut?.weight ?? weight ?? cur?.weight ?? fam.defaultWeight,
                                 italic: cut.map { $0.italic && fam.hasItalic } ?? keepItalic)
        let on: Bool
        if let cur, cut != nil {
            let has = fam.resolve(weight: cur.weight, italic: cur.italic)
            on = has.face.ps == target.face.ps && has.weight == target.weight
        } else {
            on = cur != nil
        }
        let shows = on ? fam.resolve(weight: cur!.weight, italic: cur!.italic)
            : cut != nil ? target : fam.resolve(weight: weight ?? fam.defaultWeight, italic: false)
        let ui = FontCatalog.font(shows.face.ps, weight: shows.weight, size: 22) ?? .systemFont(ofSize: 22, weight: .bold)
        var title = fam.title
        if cut != nil {
            title += " " + loc(FontPicking.weightName(((target.weight ?? target.face.weight) / 100).rounded() * 100))
            if target.face.italic { title += " " + loc("Italic") }
        }
        return tile(font: ui, title: title, key: fam.id, on: on) {
            pick(FontChoice(font: style.font, name: target.face.ps, weight: target.weight))
        }
    }

    /// The screenshots' demo modes: large, searching, a cut found and picked, nothing found.
    private func demo() async {
        guard let mode = Demo.mode, mode.hasPrefix("fonts"), mode != "fonts" else { return }
        try? await Task.sleep(for: .seconds(1.5))
        guard mode != "fontstall" else { return grow(true) }
        FilesPicker.open = true
        searching = true
        search = mode == "fontsnone" ? "moje firemni" : "figtree extrabold"
        guard mode == "fontspicked" else { return }
        try? await Task.sleep(for: .seconds(2))
        if case .family(let f, let c)? = FontSearch.find(search, in: FontCatalog.families).first {
            let r = f.resolve(weight: c?.weight ?? f.defaultWeight, italic: false)
            tapped(f.id, on: false) { pick(FontChoice(font: style.font, name: r.face.ps, weight: r.weight)) }
        }
    }

    /// Tap picks it; a second tap on the font you have (a double tap) likes it, or unlikes it.
    private func tile(font: UIFont, title: String, key: String, on: Bool, _ select: @escaping () -> Void) -> some View {
        let isLiked = liked.contains(key)
        return VStack(spacing: 4) {
            Text(verbatim: shown)
                .font(Font(font as CTFont))
                .lineLimit(1).minimumScaleFactor(0.4)
                .frame(maxWidth: .infinity)
            Text(verbatim: title).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                .opacity(0.7)
        }
        .foregroundStyle(on ? .black : .white)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: 60)
        .background(on ? Theme.accent : Theme.panel2, in: RoundedRectangle(cornerRadius: 12))
        .overlay(alignment: .topTrailing) {
            if isLiked {
                Image(systemName: "heart.fill").font(.system(size: 8, weight: .bold))
                    .foregroundStyle(on ? .black : Theme.accent)
                    .padding(5)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .onTapGesture { tapped(key, on: on, select: select) }
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(title)
    }

    private func tapped(_ key: String, on: Bool, select: () -> Void) {
        let now = Date()
        shrinking?.cancel()
        if on, let l = lastTap, l.key == key, now.timeIntervalSince(l.time) < 0.4 {
            toggleLike(key)
            lastTap = nil
            return
        }
        if !on { select() }
        lastTap = (key, now)
        shrinkSoon()
    }

    private func toggleLike(_ key: String) {
        var l = liked
        if let i = l.firstIndex(of: key) { l.remove(at: i) } else { l.append(key) }
        likedRaw = l.joined(separator: ",")
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }
}
