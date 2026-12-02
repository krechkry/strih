import SwiftUI
import UIKit

/// Mac: the Find a feature window (block 27). A dark rounded card in the upper middle of the window: the search
/// field with the cursor in it, under it the list in groups, the picked row in lime. Typing filters, Up and Down
/// move, Return or a click applies and closes, Escape (or a click beside it) closes.
struct FeatureFinderView: View {
    let features: [Feature]
    /// What is selected, in the corner ("Video clip", "Clips: 3"). nil: home screen.
    var selection: String? = nil
    /// The filter pictures (on the selected clip), loaded once the window is open.
    var filterPictures: (([LookFilter]) async -> [String: UIImage])? = nil
    var initialQuery = ""
    /// Clips selected (how many): the footer says Cmd or Shift-click adds more, or how many will change.
    var clipsHint = 0
    let close: () -> Void

    @Environment(\.mac) private var mac
    @State private var query = ""
    @State private var picked = 0
    @State private var pictures: [String: UIImage] = [:]
    @State private var hovered: String?

    private var groups: [(group: FeatureGroup, items: [Feature])] { FeatureSearch.results(query, in: features) }

    /// The list's own height: the rows, the group headings, the margins (at least room for "nothing found").
    private var contentHeight: CGFloat {
        let g = groups
        let rows = CGFloat(g.reduce(0) { $0 + $1.items.count })
        return max(mac.pt(64), rows * (mac.pt(36) + 2) + CGFloat(g.count) * mac.pt(30) + mac.pt(12))
    }
    private var flat: [Feature] { groups.flatMap(\.items) }
    /// The first row that works on the selection (-1: none, every result is grey; block 29 critic round 2 K-1).
    private var firstUsable: Int { flat.firstIndex { $0.unavailable == nil } ?? -1 }

    var body: some View {
        GeometryReader { geo in
            let width = min(mac.pt(600), geo.size.width - 40)
            let most = min(mac.pt(600), max(geo.size.height * 0.66 - mac.pt(110), mac.pt(160)))
            // a short list (home, a narrow search) makes the window shorter
            let listHeight = min(most, contentHeight)
            ZStack(alignment: .top) {
                Color.black.opacity(0.45)
                    .contentShape(Rectangle())
                    .onTapGesture { close() }
                card(listHeight: listHeight)
                    .frame(width: width)
                    .padding(.top, max(20, geo.size.height * 0.12))
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .onAppear { query = initialQuery }
        .onChange(of: query) { _, _ in picked = firstUsable }
        .task { await loadPictures() }
    }

    private func card(listHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            searchRow
            Rectangle().fill(Theme.line).frame(height: 1)
            list.frame(height: listHeight)
            Rectangle().fill(Theme.line).frame(height: 1)
            footer
        }
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: mac.pt(16)))
        .overlay(RoundedRectangle(cornerRadius: mac.pt(16)).strokeBorder(Color.white.opacity(0.12)))
        .clipShape(RoundedRectangle(cornerRadius: mac.pt(16)))
        .shadow(color: .black.opacity(0.55), radius: 30, y: 12)
    }

    // MARK: Search

    private var searchRow: some View {
        HStack(spacing: mac.pt(10)) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: mac.pt(16), weight: .bold))
                .foregroundStyle(Theme.accent)
            FinderField(text: $query, placeholder: loc("Find a feature"), size: mac.pt(17),
                        onMove: move, onSubmit: apply, onCancel: close)
                .frame(height: mac.pt(28))
            if let selection {
                Text(verbatim: selection)
                    .font(.system(size: mac.pt(11), weight: .bold))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
                    .padding(.horizontal, mac.pt(9)).padding(.vertical, mac.pt(4))
                    .background(Theme.panel2, in: Capsule())
                    .help(loc("What it works on"))
            }
        }
        .padding(.horizontal, mac.pt(16))
        .frame(height: mac.pt(54))
    }

    // MARK: List

    private var list: some View {
        let groups = self.groups
        let flat = groups.flatMap(\.items)
        let pickedID = flat.indices.contains(picked) ? flat[picked].id : nil
        return ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2, pinnedViews: []) {
                    if flat.isEmpty {
                        Text(String(format: loc("Nothing like \u{201C}%@\u{201D}. Some things show once you select a clip."), query))
                            .font(.system(size: mac.pt(13), weight: .semibold))
                            .foregroundStyle(Theme.muted)
                            .padding(mac.pt(16))
                    }
                    ForEach(groups, id: \.group) { g in
                        HStack(spacing: mac.pt(6)) {
                            Image(systemName: g.group.icon).font(.system(size: mac.pt(11), weight: .heavy))
                            Text(g.group.title).font(.system(size: mac.pt(11), weight: .heavy)).textCase(.uppercase)
                            Text(verbatim: "\(g.items.count)").font(.system(size: mac.pt(10), weight: .bold)).opacity(0.6)
                        }
                        .foregroundStyle(.white.opacity(0.55))
                        .padding(.horizontal, mac.pt(10))
                        .padding(.top, mac.pt(10)).padding(.bottom, mac.pt(3))
                        ForEach(g.items) { f in
                            row(f, picked: f.id == pickedID)
                                .id(f.id)
                        }
                    }
                }
                .padding(.leading, mac.pt(8))
                .padding(.trailing, mac.pt(14))   // the scroll bar beside the rows, not over them (K-11)
                .padding(.bottom, mac.pt(8))
            }
            .scrollIndicators(.visible)
            .onChange(of: picked) { _, _ in
                guard let pickedID else { return }
                scroll.scrollTo(pickedID)
            }
        }
    }

    private func row(_ f: Feature, picked: Bool) -> some View {
        // a grey row is never lit (it can't be applied): only its icon and name fade, the reason stays readable
        let grey = f.unavailable != nil
        let on = picked && !grey
        return Button { run(f) } label: {
            HStack(spacing: mac.pt(10)) {
                Group {
                    preview(f, on: on)
                        .frame(width: mac.pt(34), height: mac.pt(26))
                        .clipShape(RoundedRectangle(cornerRadius: mac.pt(6)))
                    Text(verbatim: f.name)
                        .font(.system(size: mac.pt(13), weight: .bold))
                        .lineLimit(1)
                }
                .opacity(grey ? 0.45 : 1)
                Spacer(minLength: mac.pt(8))
                if f.on {
                    Image(systemName: "checkmark")
                        .font(.system(size: mac.pt(11), weight: .heavy))
                        .foregroundStyle(on ? .black : Theme.accent)
                }
                if let detail = f.detail {
                    Text(verbatim: detail)
                        .font(.system(size: mac.pt(11), weight: .semibold))
                        .foregroundStyle(on ? .black.opacity(0.6) : Theme.muted)
                        .lineLimit(1)
                        .opacity(grey ? 0.6 : 1)
                }
                if let why = f.unavailable {
                    Text(verbatim: why)
                        .font(.system(size: mac.pt(11), weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1)
                        .padding(.horizontal, mac.pt(7)).padding(.vertical, mac.pt(2))
                        .background(Theme.panel2, in: Capsule())
                }
            }
            .foregroundStyle(on ? .black : .white)
            .padding(.horizontal, mac.pt(8))
            .frame(height: mac.pt(36))
            .background(on ? Theme.accent : (hovered == f.id ? Color.white.opacity(grey ? 0.04 : 0.07) : .clear),
                        in: RoundedRectangle(cornerRadius: mac.pt(9)))
            .contentShape(RoundedRectangle(cornerRadius: mac.pt(9)))
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hovered = f.id } else if hovered == f.id { hovered = nil }
        }
    }

    @ViewBuilder
    private func preview(_ f: Feature, on: Bool) -> some View {
        switch f.preview {
        case .style(let st):
            ZStack {
                Theme.bg
                StyleSample(style: st, size: mac.pt(14))
            }
        case .filter(let id):
            if let img = pictures[id] {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                symbol(f.symbol, on: on)
            }
        case .symbol(let s):
            symbol(s, on: on)
        }
    }

    private func symbol(_ name: String, on: Bool) -> some View {
        ZStack {
            on ? Color.black.opacity(0.12) : Theme.panel2
            Image(systemName: name)
                .font(.system(size: mac.pt(13), weight: .bold))
                .foregroundStyle(on ? .black : Theme.accent)
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: mac.pt(14)) {
            hint("\u{2191}\u{2193}", "choose")
            // everything found is grey: say what to do instead of promising Return
            if !flat.isEmpty && firstUsable < 0, let why = flat.first?.unavailable {
                Text(verbatim: why).foregroundStyle(.white.opacity(0.8))
            } else {
                hint("\u{21A9}", "apply")
            }
            hint("esc", "close")
            Spacer(minLength: 0)
            if clipsHint > 0 {
                Text(clipsHint > 1 ? String(format: loc("Changes %lld clips"), clipsHint)
                                   : loc("\u{2318} or \u{21E7}-click adds clips"))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .font(.system(size: mac.pt(11), weight: .semibold))
        .foregroundStyle(Theme.muted)
        .padding(.horizontal, mac.pt(16))
        .frame(height: mac.pt(30))
    }

    private func hint(_ key: String, _ what: String) -> some View {
        HStack(spacing: mac.pt(5)) {
            Text(verbatim: key)
                .font(.system(size: mac.pt(10), weight: .heavy))
                .foregroundStyle(.white.opacity(0.8))
                .padding(.horizontal, mac.pt(5)).padding(.vertical, mac.pt(1))
                .background(Theme.panel2, in: RoundedRectangle(cornerRadius: mac.pt(4)))
            Text(loc(what))
        }
    }

    // MARK: Keys and clicks

    /// Up and down: the next row that works (grey ones are passed over).
    private func move(_ d: Int) {
        let list = flat
        let n = list.count
        guard n > 0, firstUsable >= 0 else { return }
        var k = picked
        for _ in 0..<n {
            k = (k + d + n) % n
            if list[k].unavailable == nil { picked = k; return }
        }
    }

    private func apply() {
        let list = flat
        guard list.indices.contains(picked) else { return }
        run(list[picked])
    }

    private func run(_ f: Feature) {
        // grey: it doesn't work on the selection (its reason is on the row)
        guard f.unavailable == nil else { return }
        close()
        // after the window is gone, so a panel or picker the feature opens isn't covered
        DispatchQueue.main.async { f.run() }
    }

    private func loadPictures() async {
        guard let filterPictures else { return }
        let ids: [String] = features.compactMap { if case .filter(let id) = $0.preview { return id }; return nil }
        guard !ids.isEmpty else { return }
        let list = ids.map { id in FilterLibrary.pick(id) }
        pictures = await filterPictures(list)
    }
}

/// The search field: a plain text field that also takes Up, Down, Return and Escape for the list (a SwiftUI field
/// leaves the arrows to the text).
private struct FinderField: UIViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let size: CGFloat
    let onMove: (Int) -> Void
    let onSubmit: () -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeUIView(context: Context) -> KeyField {
        let f = KeyField()
        f.borderStyle = .none
        f.textColor = .white
        f.tintColor = UIColor(Theme.accent)
        f.autocorrectionType = .no
        f.autocapitalizationType = .none
        f.spellCheckingType = .no
        f.returnKeyType = .go
        f.delegate = context.coordinator
        f.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        f.setContentHuggingPriority(.defaultLow, for: .horizontal)
        f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        DispatchQueue.main.async {
            f.becomeFirstResponder()
            // the cursor after what is typed already (not all of it selected)
            f.selectedTextRange = f.textRange(from: f.endOfDocument, to: f.endOfDocument)
        }
        return f
    }

    func updateUIView(_ f: KeyField, context: Context) {
        if f.text != text { f.text = text }
        f.font = .systemFont(ofSize: size, weight: .semibold)
        f.attributedPlaceholder = NSAttributedString(string: placeholder, attributes: [
            .foregroundColor: UIColor.white.withAlphaComponent(0.38),
            .font: UIFont.systemFont(ofSize: size, weight: .semibold),
        ])
        f.onMove = onMove
        f.onSubmit = onSubmit
        f.onCancel = onCancel
        context.coordinator.text = $text
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }

        @objc func changed(_ f: UITextField) { text.wrappedValue = f.text ?? "" }

        func textFieldShouldReturn(_ f: UITextField) -> Bool {
            (f as? KeyField)?.onSubmit?()
            return false
        }
    }

    final class KeyField: UITextField {
        var onMove: ((Int) -> Void)?
        var onSubmit: (() -> Void)?
        var onCancel: (() -> Void)?

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            for p in presses {
                switch p.key?.keyCode {
                case .keyboardUpArrow: onMove?(-1); return
                case .keyboardDownArrow: onMove?(1); return
                case .keyboardEscape: onCancel?(); return
                case .keyboardReturnOrEnter, .keypadEnter: onSubmit?(); return
                default: break
                }
            }
            super.pressesBegan(presses, with: event)
        }
    }
}
