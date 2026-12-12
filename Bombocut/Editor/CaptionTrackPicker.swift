import SwiftUI

/// Where captions go when the project has captions already: a card over the picture (the timeline stays in view)
/// with a row per captions track (its first words in its own look, so you see which track is which) and one for a
/// new track. The picked track's lane lights up on the timeline, a new
/// track shows as a dashed lane, so you see where the captions will land before anything is made.
struct CaptionTrackPicker: View {
    @ObservedObject var model: EditorModel
    @State private var shown = false

    private var pick: EditorModel.CaptionTrackPick? { model.captionTrackPick }

    var body: some View {
        VStack(spacing: 0) {
            card
                .padding(.top, 64)
                .padding(.horizontal, 20)
            Spacer(minLength: 0)
        }
        .background(alignment: .top) {
            // taps outside the card do nothing (the timeline is there to look at, not to edit, while picking)
            Color.black.opacity(0.001).ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {}
        }
        .onAppear { withAnimation(.spring(duration: 0.25, bounce: 0.15)) { shown = true } }
    }

    /// One row of the list (a track or the new one).
    private static let rowHeight: CGFloat = 40
    private static let rowGap: CGFloat = 6
    /// Track rows shown at once; more scroll (the new track row below them always stays in view).
    private static let rowsShown = 5

    private var card: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                circleButton("xmark", fill: Theme.panel2, ink: .white, label: "Cancel") { model.captionTrackPick = nil }
                    .padding(.leading, 6)
                Spacer()
                VStack(spacing: 1) {
                    Text(loc(pick?.clip != nil ? "Captions for this clip" : "Captions")).font(.pHeadline.weight(.heavy))
                    Text(loc("Pick a captions track or make a new one"))
                        .font(.pCaption.weight(.semibold)).foregroundStyle(Theme.muted)
                        .lineLimit(1).minimumScaleFactor(Device.mac ? max(0.7, 0.9) : 0.7)
                }
                Spacer()
                // something is always picked (a track or the new one): the check is lit, a step in from the edge
                // so it doesn't sit next to Export (dimmed meanwhile)
                circleButton("checkmark", fill: Theme.accent, ink: .black, label: "OK") { model.confirmCaptionTrackPick() }
                    .padding(.trailing, 6)
            }
            // the tracks top to bottom as they lie on the timeline, the new one below them (where its dashed lane is)
            let n = model.project.captionTracks.count
            ScrollViewReader { reader in
                ScrollView(.vertical) {
                    // lazy: only the rows in view draw their sample, so a project with many tracks opens as fast
                    LazyVStack(spacing: Self.rowGap) {
                        ForEach(Array(model.project.captionTracks.indices), id: \.self) { k in
                            trackRow(k).id(k)
                        }
                    }
                }
                .scrollIndicators(n > Self.rowsShown ? .visible : .hidden)
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: CGFloat(min(n, Self.rowsShown)) * (Self.rowHeight + Self.rowGap) - Self.rowGap)
                .onAppear { if let k = pick?.choice { reader.scrollTo(k, anchor: .center) } }
                // Mac: picked with the arrow keys
                .onChange(of: pick?.choice) { _, k in if Device.mac, let k { withAnimation { reader.scrollTo(k) } } }
            }
            row(loc("New track"), icon: "plus", on: pick != nil && pick?.choice == nil) { choose(nil) }
                .padding(.top, -6)
            Text(loc(note))
                .font(.pFootnote.weight(.semibold))
                .foregroundStyle(model.captionTrackPickReplaces ? .orange : Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: 420)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(Theme.line))
        .shadow(color: .black.opacity(0.5), radius: 20, y: 8)
        .scaleEffect(shown ? 1 : 0.94)
        .opacity(shown ? 1 : 0)
    }

    /// What the check will do with this pick.
    private var note: String {
        guard let p = pick else { return "" }
        if p.choice == nil {
            return p.clip != nil ? "Makes a new captions track with its own style, for this clip only."
                : "Makes a new captions track with its own style. The other captions stay as they are."
        }
        if p.clip == nil { return "Opens this track to edit it." }
        return model.captionTrackPickReplaces ? "Replaces this clip's lines on this track. Undo brings them back."
            : "Adds this clip's captions to this track, in its style."
    }

    /// "Čeština", or "Čeština 2" for the second track in the same language.
    private func trackName(_ k: Int) -> String {
        let tracks = model.project.captionTracks
        let code = tracks[k].language
        let name = CaptionLanguage.all.first { $0.code == code }?.name ?? code.uppercased()
        let same = tracks.indices.filter { tracks[$0].language == code }
        guard same.count > 1, let n = same.firstIndex(of: k) else { return name }
        return "\(name) \(n + 1)"
    }

    private func choose(_ k: Int?) {
        guard var p = model.captionTrackPick, p.choice != k else { return }
        p.choice = k
        withAnimation(.easeOut(duration: 0.18)) { model.captionTrackPick = p }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    /// A track: its first words drawn in its look (font, colors, outline, box, highlight) by the caption renderer,
    /// like the preset cards, on a dim gray like footage; the language small on the right.
    private func trackRow(_ k: Int) -> some View {
        let track = model.project.captionTracks[k]
        let on = pick?.choice == k
        let name = trackName(k)
        return Button { choose(k) } label: {
            HStack(spacing: 10) {
                Group {
                    if let img = PresetSample.image(track.style, text: Self.firstWords(track)) {
                        Image(uiImage: img).resizable().scaledToFit()
                    } else {
                        Image(systemName: "captions.bubble").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: Self.rowHeight - 10, alignment: .leading)
                .opacity(track.isOff ? 0.4 : 1)
                Text(verbatim: name).font(.pCaption2.weight(.bold)).foregroundStyle(Theme.muted)
                    .lineLimit(1).fixedSize()
                check(on)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: Self.rowHeight, maxHeight: Self.rowHeight)
            .background(LinearGradient(colors: [Color(white: 0.3), Color(white: 0.17)], startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(on ? Theme.accent : Theme.line, lineWidth: on ? 2.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: name))
    }

    /// The track's first few words (its first line, cut short to fit a row); a sample line when it has none yet.
    static func firstWords(_ track: Captions) -> String {
        let line = track.cues.lazy
            .map { $0.text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
        guard let words = line?.split(separator: " ").map(String.init), !words.isEmpty else { return loc("Ride with us") }
        var out = words[0]
        for w in words.dropFirst() {
            guard out.count + 1 + w.count <= 22 else { break }
            out += " " + w
        }
        return out
    }

    private func row(_ title: String, icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 15, weight: .bold)).frame(width: 20)
                Text(verbatim: title).font(.pSubheadline.weight(.bold)).lineLimit(1)
                Spacer(minLength: 0)
                check(on)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: Self.rowHeight, maxHeight: Self.rowHeight)
            .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(on ? Theme.accent : .clear, lineWidth: 2.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// The picked row's mark: a lime check (room kept when not picked, so rows line up).
    private func check(_ on: Bool) -> some View {
        Image(systemName: "checkmark").font(.system(size: 13, weight: .heavy))
            .foregroundStyle(Theme.accent)
            .opacity(on ? 1 : 0)
            .frame(width: 16)
    }

    private func circleButton(_ icon: String, fill: Color, ink: Color, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.ms(15, weight: .bold)).foregroundStyle(ink)
                .frame(width: 36, height: 36)
                .background(fill, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(loc(label))
    }
}

/// The picked captions track on the timeline while picking: the part the captions will cover, dashed lime.
struct CaptionPickMark: View {
    let range: ClosedRange<Double>
    let px: CGFloat
    /// A new track: its name inside the mark.
    var label: String? = nil

    var body: some View {
        let w = max(10, CGFloat(range.upperBound - range.lowerBound) * px)
        RoundedRectangle(cornerRadius: 4)
            .fill(Theme.accent.opacity(0.15))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
            .overlay(alignment: .leading) {
                if let label {
                    Label(label, systemImage: "plus")
                        .font(.ms(9, weight: .heavy)).foregroundStyle(Theme.accent)
                        .lineLimit(1)
                        .padding(.leading, 5)
                }
            }
            .frame(width: w, height: CaptionLane.height)
            .offset(x: CGFloat(range.lowerBound) * px)
            .allowsHitTesting(false)
    }
}
